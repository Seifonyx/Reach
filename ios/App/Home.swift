import Combine
import SwiftUI

/// The PC at a glance, and everything that needs no look at its screen.
struct HomeView: View {
    @ObservedObject var model: Model
    @State private var asks: Power?
    @State private var removes = false
    @State private var volume = 0.0
    @State private var sliding = false
    private var there: Bool { model.state == .connected }
    private var person: Bool { there && model.status?.nobody != true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    computer
                    if person { sound; quick; more; apps } else if there { quick }
                }
                .padding(.horizontal, 16).padding(.bottom, 32).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .background { Look.back.ignoresSafeArea(); Behind(model: model).frame(width: 0, height: 0) }
            .navigationTitle("Reach")
            .background { if model.demo { Color.clear.accessibilityElement().accessibilityIdentifier("sound check").accessibilityValue(model.heard) } }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingsView(model: model) } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings").accessibilityIdentifier("settings") } }
            .refreshable { model.loadWindows(); model.loadApps() }
        }
        .confirmationDialog(question, isPresented: Binding(get: { asks != nil }, set: { if !$0 { asks = nil } }), titleVisibility: .visible, presenting: asks) { p in
            Button(name(p), role: p == .sleep ? nil : .destructive) { model.power(p) }
        } message: { p in Text(p == .sleep ? "You can't wake it from here. Someone has to press a key on the PC." : p == .restart ? "Unsaved work on the PC may be lost. Reach is back after about a minute." : "Unsaved work on the PC may be lost, and someone has to turn it on again.") }
    }
    private var question: String { switch asks { case .sleep: "Put the PC to sleep?"; case .restart: "Restart the PC?"; default: "Shut the PC down?" } }
    private func name(_ p: Power) -> String { switch p { case .sleep: "Sleep"; case .restart: "Restart"; default: "Shut down" } }

    // MARK: the PC

    private var computer: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "desktopcomputer").font(.system(size: 26)).foregroundStyle(there ? Look.accent : Look.quiet).frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.pc?.name ?? "").font(.title3.weight(.semibold)).lineLimit(1)
                    Text(line).font(.subheadline).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("state")
                    if person, let f = model.status?.front, !f.isEmpty { Text(f).font(.subheadline).foregroundStyle(Look.quiet).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if model.state != .off {
                    Menu { Button("Disconnect", systemImage: "xmark") { model.disconnect() } } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 32, alignment: .topTrailing).contentShape(Rectangle()) }.foregroundStyle(Look.quiet).accessibilityLabel("More")
                }
            }
            if model.state == .off || there {
                Button { if there { model.openScreen() } else { model.connect() } } label: { Text(there ? "Open screen" : "Connect").font(.headline).frame(maxWidth: .infinity).frame(height: 50) }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black).accessibilityIdentifier("open")
            } else {
                HStack(spacing: 12) { ProgressView().tint(.white); Text("It opens as soon as the PC answers").font(.subheadline).foregroundStyle(Look.quiet) }.frame(height: 50)
            }
        }
        .padding(18).card()
    }
    private var line: String {
        switch model.state {
        case .off: return model.ended ?? "Not connected"
        case .looking, .interrupted: return model.trouble ?? (model.state == .looking ? "Looking for it" : "Connection lost, trying again")
        case .connected:
            var s = [model.far ? "From outside" : "At home"]
            if let b = model.status?.battery { s.append("\(b)%" + (model.status?.charging == true ? ", charging" : " battery")) }
            if model.status?.nobody == true { s = ["Nobody is signed in. Open the screen to sign in."] } else if model.status?.locked == true { s.append("locked") }
            return s.joined(separator: ", ")
        }
    }

    // MARK: sound

    private var sound: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { model.mute() } label: { Image(systemName: model.status?.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 44, height: 44) }
                    .foregroundStyle(model.status?.muted == true ? Look.accent : .white).accessibilityLabel(model.status?.muted == true ? "Sound on" : "Mute the PC")
                Slider(value: $volume, in: 0...100, step: 1) { on in sliding = on; if !on { model.volume(Int(volume)) } }.accessibilityLabel("The PC's volume").accessibilityIdentifier("volume")
                Text("\(Int(volume))").font(.subheadline.monospacedDigit()).foregroundStyle(Look.quiet).frame(width: 32, alignment: .trailing)
            }
            HStack(spacing: 36) {
                key("backward.fill", "Previous", 177); key("playpause.fill", "Play or pause", 179); key("forward.fill", "Next", 176)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10).card()
        .onAppear { volume = Double(model.status?.volume ?? 0) }
        .onChange(of: model.status?.volume) { _, v in if !sliding, let v { volume = Double(v) } }
    }
    private func key(_ icon: String, _ name: String, _ vk: Int) -> some View {
        Button { model.media(vk) } label: { Image(systemName: icon).font(.system(size: 20)).frame(width: 52, height: 44) }.foregroundStyle(.white).accessibilityLabel(name)
    }

    // MARK: power

    private var quick: some View {
        HStack(spacing: 10) {
            if person { tile("lock.fill", "Lock") { model.power(.lock) }; tile("display", "Screen off") { model.power(.screenOff) } }
            tile("moon.fill", "Sleep") { asks = .sleep }
            Menu { Button("Restart", systemImage: "arrow.clockwise") { asks = .restart }; Button("Shut down", systemImage: "power", role: .destructive) { asks = .shutDown } } label: { face("power", "Power") }.buttonStyle(Press()).accessibilityIdentifier("power")
        }
    }
    private func tile(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View { Button(action: act) { face(icon, name) }.buttonStyle(Press()).accessibilityIdentifier(name) }
    private func face(_ icon: String, _ name: String) -> some View {
        VStack(spacing: 8) { Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 22); Text(name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8) }
            .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 74).card()
    }

    // MARK: files, windows, clipboard

    private var more: some View {
        VStack(spacing: 0) {
            NavigationLink { FilesView(model: model, path: "", title: "Files") } label: { row("folder.fill", "Files", busy) }.accessibilityIdentifier("files")
            Divider().overlay(Look.line).padding(.leading, 52)
            NavigationLink { WindowsView(model: model) } label: { row("macwindow.on.rectangle", "Open windows", model.windows.isEmpty ? "" : "\(model.windows.count)") }.accessibilityIdentifier("windows")
            Divider().overlay(Look.line).padding(.leading, 52)
            Menu {
                Button("Send this iPhone's to the PC", systemImage: "arrow.up.doc") { model.sendClip() }
                Button("Get the PC's", systemImage: "arrow.down.doc") { model.fetchClip() }
            } label: { row("doc.on.clipboard.fill", "Clipboard", model.share ? "Shared" : "") }.accessibilityIdentifier("clipboard")
        }
        .buttonStyle(Press()).card()
    }
    private var busy: String {
        guard let t = model.transfers.first(where: { $0.state == .running }) else { return "" }
        return (t.incoming ? "Getting" : "Sending") + (t.size > 0 ? " \(t.done * 100 / t.size)%" : "")
    }
    private func row(_ icon: String, _ name: String, _ note: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Look.accent).frame(width: 24)
            Text(name); Spacer()
            Text(note).font(.subheadline.monospacedDigit()).foregroundStyle(Look.quiet)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Look.quiet.opacity(0.7))
        }.foregroundStyle(.white).padding(.horizontal, 14).frame(height: 54).contentShape(Rectangle())
    }

    // MARK: apps

    private var apps: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("Apps and games").font(.headline); Spacer(); NavigationLink("All") { AppsView(model: model) }.font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 32, alignment: .trailing).accessibilityIdentifier("all apps") }
            if model.favourites.isEmpty { Text("What you start stands here next time.").font(.subheadline).foregroundStyle(Look.quiet) }
            else { AppGrid(model: model, apps: model.favourites) }
        }.padding(16).card()
    }
}

struct AppGrid: View {
    @ObservedObject var model: Model
    let apps: [AppItem]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 70, maximum: 110), spacing: 8, alignment: .top)], spacing: 18) {
            ForEach(apps) { a in
                Button { model.start(a) } label: {
                    VStack(spacing: 7) { AppIcon(icons: model.icons, app: a); Text(a.name).font(.caption).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center) }.frame(maxWidth: .infinity).contentShape(Rectangle())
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
                    }.foregroundStyle(w.small ? Look.quiet : .white).contentShape(Rectangle())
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

/// What lies behind the PC's screen or the lock must not be there for VoiceOver either. SwiftUI's own "hidden" stops at a
/// NavigationStack (seen in the tests), so this tells the navigation controller itself.
struct Behind: UIViewControllerRepresentable {
    let model: Model
    func makeUIViewController(context: Context) -> Watch { Watch(model) }
    func updateUIViewController(_ c: Watch, context: Context) { c.look() }
    final class Watch: UIViewController {
        private var hidden = false, kept: AnyCancellable?
        init(_ m: Model) {
            super.init(nibName: nil, bundle: nil)
            kept = m.$open.combineLatest(m.guardian.$locked).sink { [weak self] in self?.hidden = $0 || $1; self?.look() }
        }
        required init?(coder: NSCoder) { nil }
        override func didMove(toParent p: UIViewController?) { super.didMove(toParent: p); look() }
        override func viewDidAppear(_ a: Bool) { super.viewDidAppear(a); look() }
        func look() { navigationController?.view.accessibilityElementsHidden = hidden }
    }
}

// MARK: pieces used everywhere

extension View {
    func card() -> some View { background(Look.raised, in: RoundedRectangle(cornerRadius: 18)) }
}
struct Press: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.opacity(c.isPressed ? 0.55 : 1) } }
struct Nothing: View {
    let icon: String, text: String
    var body: some View { VStack(spacing: 14) { Image(systemName: icon).font(.system(size: 30)); Text(text).font(.subheadline).multilineTextAlignment(.center) }.foregroundStyle(Look.quiet).padding(40).frame(maxWidth: .infinity) }
}
