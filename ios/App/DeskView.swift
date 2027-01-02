import SwiftUI
import UIKit

/// One PC in use: upright a small laptop, its picture on top and keys below. Sideways the picture has the whole screen.
struct DeskView: View {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    enum Mode: Hashable { case pad, keys, apps, files, power }
    @StateObject private var pilot = Pilot()
    @State private var mode = Mode.pad
    /// The iPhone's own keyboard.
    @State private var typing = false
    @State private var searching = false
    @State private var under = 0.0
    @State private var louder = false
    @State private var quiet: DispatchWorkItem?
    @State private var grown = false
    @State private var from = CGRect.zero
    @State private var asks: Power?
    private var there: Bool { machine.there }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, h = g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom
            let side = w > h, top = side ? 0 : g.safeAreaInsets.top, high = side ? h : min(w / aspect, h * 0.42)
            let k = grown || side || from.width < 1 ? 1 : from.width / w, chin = 32.0
            ZStack(alignment: .topLeading) {
                Color.black.opacity(grown ? 1 : 0)
                Desk(model: model, machine: machine, pilot: pilot, sideways: side, keyboard: $typing)
                    .frame(width: w, height: high).overlay { over(side) }
                    .scaleEffect(k, anchor: .topLeading).offset(x: k == 1 ? 0 : from.minX, y: k == 1 ? top : from.minY)
                if side { edge(w, h) } else {
                    back.frame(width: w, height: chin).offset(y: top + high).opacity(grown ? 1 : 0).animation(Look.ease.delay(grown ? 0.24 : 0), value: grown)
                    deck(bottom: searching && under > 0 ? under + 8 : max(g.safeAreaInsets.bottom, 10)).frame(width: w, height: h - top - high - chin).offset(y: grown ? top + high + chin : h + 20)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading).ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .statusBarHidden(sideways).persistentSystemOverlays(sideways ? .hidden : .automatic)
        .onAppear(perform: arrive).onChange(of: model.stage) { _, s in if s == .closing { go() } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard let f = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
            withAnimation(Look.ease) { under = max(0, UIScreen.main.bounds.height - f.minY) }
        }
        .asking($asks, machine) { mode = .pad; model.leave() }
    }
    private var aspect: Double { let s = machine.screen; return s.width > 0 && s.height > 0 ? Double(s.width) / Double(s.height) : 16 / 9 }
    @Environment(\.verticalSizeClass) private var tall
    private var sideways: Bool { tall == .compact }

    // MARK: from its shelf, and back

    private func arrive() {
        switch model.stage {
        case .opening:
            from = model.spots[machine.id] ?? .zero
            withAnimation(Look.open) { grown = true } completion: { opened() }
            DispatchQueue.main.asyncAfter(deadline: .now() + (ProcessInfo.processInfo.arguments.contains("-slow") ? 7 : 0.7)) { opened() }      // a movement that is cut off says nothing
        case .closing: model.landed()
        default: grown = true
        }
    }
    private func opened() { if model.stage == .opening { model.stage = .desk } }
    private func go() {
        typing = false; searching = false; pilot.whole()
        // The shelves are there again only now: a moment later they know where this PC stands.
        DispatchQueue.main.async {
            from = model.spots[machine.id] ?? .zero
            withAnimation(Look.shut) { grown = false } completion: { model.landed() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.landed() }
        }
    }

    // MARK: on the picture

    @ViewBuilder private func over(_ side: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if !there, grown { waiting.transition(.opacity) } else if machine.screen.locked { locked }
            VStack(alignment: .leading, spacing: 6) {
                if !model.slow.isEmpty, there { Label(model.slow, systemImage: "wifi.exclamationmark").monospacedDigit().accessibilityIdentifier("slow").note() }
                if model.showsNumbers, !model.numbers.isEmpty { Text(model.numbers).monospacedDigit().lineSpacing(2).accessibilityIdentifier("speed").note() }
            }.padding(8).padding(.leading, side ? 60 : 0).allowsHitTesting(false).animation(Look.ease, value: model.slow.isEmpty)
        }.animation(Look.ease, value: there)
    }
    private var waiting: some View {
        VStack(spacing: 12) {
            ProgressView().tint(Look.text)
            Text(machine.state == .off ? machine.ended ?? "Not connected" : machine.state == .interrupted ? "Connection lost, trying again" : "Looking for \(machine.name)").font(Look.name(16)).foregroundStyle(Look.text)
            if let t = machine.trouble { Text(t).font(.system(size: 14)).foregroundStyle(Look.quiet).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
            if machine.state == .off { Button("Connect") { machine.connect(patient: false) }.buttonStyle(Main(wide: false)) }
        }.padding(.horizontal, 28).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.78)).accessibilityIdentifier("waiting")
    }
    private var locked: some View {
        VStack(spacing: 6) {
            Text("The PC is at its sign-in screen").font(Look.name(16)).foregroundStyle(Look.text)
            Text("Windows shows that one only on the PC itself. To see it here, open Reach on the PC once and choose Set up.").font(.system(size: 14)).foregroundStyle(Look.quiet).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 28).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.7))
    }
    private var back: some View {
        Button { model.leave() } label: {
            HStack(spacing: 6) { Image(systemName: "chevron.left").font(Look.plain(12)); Text(machine.name).font(Look.plain(14)).lineLimit(1) }.foregroundStyle(Look.quiet).padding(.horizontal, 40).frame(maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel("Back to your PCs").accessibilityIdentifier("back")
    }

    // MARK: sideways

    private func edge(_ w: Double, _ h: Double) -> some View {
        // On the side without the camera.
        let camera = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.interfaceOrientation == .landscapeLeft
        let form = UnevenRoundedRectangle(topLeadingRadius: camera ? 0 : 12, bottomLeadingRadius: camera ? 0 : 12, bottomTrailingRadius: camera ? 12 : 0, topTrailingRadius: camera ? 12 : 0, style: .continuous)
        return VStack(spacing: 0) {
            tool("keyboard", "Keyboard", on: typing) { typing.toggle() }
            tool(model.trackpad ? "cursorarrow" : "hand.point.up.left", model.trackpad ? "Use finger" : "Use mouse") { model.trackpad.toggle(); model.say(model.trackpad ? "Slide to move the mouse, tap to click" : "Tap where you want to click, swipe to scroll") }
            tool(pilot.zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass", pilot.zoomed ? "Zoom out" : "Zoom in", on: pilot.zoomed) { pilot.zoom() }
        }
        .padding(.vertical, 6).background(Look.deck, in: form).shadow(color: .black.opacity(0.5), radius: 8)
        .frame(width: w, height: max(0, h - (typing ? under : 0)), alignment: camera ? .leading : .trailing)
    }
    private func tool(_ icon: String, _ name: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(Look.plain(18)).foregroundStyle(on ? Look.ink : Look.text).frame(width: 46, height: 40).background(on ? Look.text : .clear, in: RoundedRectangle(cornerRadius: 8)).frame(width: 56, height: 44).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityLabel(name).accessibilityIdentifier(name)
    }

    // MARK: the deck

    private func deck(bottom: Double) -> some View {
        VStack(spacing: 12) {
            if !searching { functions; strip }
            ZStack {
                switch mode {
                case .pad: Pad(pilot: pilot)
                case .keys: Keys(kind: .pc, hold: pilot.hold, nub: pilot.nub, press: typed)
                case .apps: AppsPanel(model: model, machine: machine, searching: $searching)
                case .files: FolderPanel(model: model, machine: machine)
                case .power: power
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).disabled(!there)
            if !searching { Tabs(all: [(Mode.pad, "Trackpad"), (.keys, "Keyboard"), (.apps, "Apps"), (.files, "Files")], now: mode) { mode = $0 }.padding(.top, -4) }
        }
        .padding(.horizontal, 12).padding(.top, 18).padding(.bottom, bottom).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Look.deck.overlay(alignment: .top) { UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6).fill(LinearGradient(colors: [Look.foot, Color(white: 0.15)], startPoint: .top, endPoint: .bottom)).frame(height: 7).padding(.horizontal, 52) } }
    }
    private func typed(_ k: Key) {
        switch k.what {
        case .text(let s): pilot.type(s)
        case .key(let v): pilot.press([v])
        case .chord(let l): pilot.press(l)
        case .globe: typing = true
        default: break
        }
    }

    private var functions: some View {
        HStack(spacing: 6) {
            Button { pilot.press([27]) } label: { Text("esc").font(Look.plain(15)).frame(maxWidth: .infinity).frame(height: 38) }.buttonStyle(Cap(radius: 7)).accessibilityLabel("Escape").accessibilityIdentifier("key Esc")
            key("backward.end.fill", "Previous song") { machine.press([177]) }
            key("playpause.fill", "Play or pause") { machine.press([179]) }
            key("forward.end.fill", "Next song") { machine.press([176]) }
            key("speaker.minus.fill", "Quieter") { volume(-5) }.buttonRepeatBehavior(.enabled)
            key("speaker.plus.fill", "Louder") { volume(5) }.buttonRepeatBehavior(.enabled)
            Button { mode = mode == .power ? .pad : .power } label: { sign("power") }.buttonStyle(Cap(lit: mode == .power, radius: 7)).accessibilityLabel("Power").accessibilityIdentifier("Power")
        }.disabled(!there)
    }
    private func sign(_ icon: String) -> some View { Image(systemName: icon).font(Look.plain(14)).frame(maxWidth: .infinity).frame(height: 38) }
    private func key(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View { Button(action: act) { sign(icon) }.buttonStyle(Cap(radius: 7)).accessibilityLabel(name).accessibilityIdentifier(name) }
    private func volume(_ by: Int) {
        machine.volume((machine.status?.volume ?? 50) + by)
        withAnimation(.easeOut(duration: 0.12)) { louder = true }
        quiet?.cancel(); let q = DispatchWorkItem { withAnimation(.easeOut(duration: 0.2)) { louder = false } }
        quiet = q; DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: q)
    }

    /// A small display in the metal: the windows that are open there, and the volume while it changes.
    private var strip: some View {
        let form = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return ZStack {
            WindowStrip(machine: machine).opacity(louder ? 0 : 1)
            if louder {
                let v = machine.status?.volume ?? 0
                HStack(spacing: 12) {
                    Image(systemName: v == 0 ? "speaker.fill" : "speaker.wave.2.fill").font(Look.plain(15)).frame(width: 24)
                    GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Look.raised); Capsule().fill(.white).frame(width: g.size.width * Double(v) / 100) } }.frame(height: 6)
                    Text("\(v)").font(Look.name(15)).monospacedDigit().frame(width: 32, alignment: .trailing)
                }.foregroundStyle(.white).padding(.horizontal, 14).accessibilityElement(children: .ignore).accessibilityLabel("Volume \(v)").accessibilityIdentifier("volume")
            }
        }
        .frame(height: 46).background(Color(white: 0.02), in: form).clipShape(form).overlay(form.strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.13)], startPoint: .center, endPoint: .bottom), lineWidth: 1))
    }

    private var power: some View {
        GeometryReader { g in
            let high = min(56, (g.size.height - 4 * 10 - 4) / 5)
            VStack(spacing: 10) {
                row("lock", "Lock", "", high) { machine.power(.lock) }
                row("display", "Screen off", "Keeps running", high) { machine.power(.screenOff) }
                row("moon", "Sleep", "Reach can't wake it", high) { asks = .sleep }
                row("arrow.clockwise", "Restart", "", high) { asks = .restart }
                row("power", "Shut down", "", high) { asks = .shutDown }
            }
        }
    }
    private func row(_ icon: String, _ name: String, _ note: String, _ high: Double, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 14) { Image(systemName: icon).font(Look.plain(17)).frame(width: 24); Text(name).font(Look.plain(17)); Spacer(); Text(note).font(.system(size: 14)).foregroundStyle(Look.quiet) }.padding(.horizontal, 18).frame(height: high)
        }.buttonStyle(Cap()).accessibilityIdentifier("do \(name)")
    }
}
private extension View {
    /// A few words over the picture.
    func note() -> some View { font(.system(size: 13, weight: .medium)).foregroundStyle(Look.text).padding(.horizontal, 10).padding(.vertical, 6).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8)) }
}

struct WindowStrip: View {
    @ObservedObject var machine: Machine
    // Each keeps its place whichever is in front.
    private var all: [WindowItem] { machine.windows.sorted { $0.id < $1.id } }
    var body: some View {
        GeometryReader { g in
            if all.isEmpty { Text(!machine.there ? "" : machine.person ? "Nothing open" : "Nobody is signed in there").font(Look.plain(14)).foregroundStyle(Look.quiet).frame(width: g.size.width, height: g.size.height) } else {
                ScrollViewReader { r in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) { ForEach(all) { w in
                            Button { machine.show(w) } label: {
                                HStack(spacing: 8) { WindowIcon(icons: machine.icons, window: w, size: 22); if w.front { Text(w.title).font(Look.plain(14)).foregroundStyle(.white).lineLimit(1); Spacer(minLength: 0) } }
                                    .padding(.horizontal, 9).frame(minWidth: w.front ? 130 : 40, maxWidth: w.front ? .infinity : nil).frame(height: 36).background(w.front ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 6)).opacity(w.small ? 0.5 : 1).contentShape(Rectangle())
                            }.buttonStyle(Press()).accessibilityLabel(w.title).accessibilityIdentifier("window \(w.title)").accessibilityAddTraits(w.front ? .isSelected : []).id(w.id)
                                .contextMenu { Button("Close", systemImage: "xmark", role: .destructive) { machine.close(w) } }
                        } }.padding(.horizontal, 5).frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .leading)
                    }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                        .onChange(of: all.first { $0.front }?.id) { _, i in if let i { withAnimation(Look.ease) { r.scrollTo(i) } } }
                }
            }
        }.animation(Look.ease, value: machine.windows)
    }
}

// MARK: the trackpad

struct Pad: View {
    @ObservedObject var pilot: Pilot
    var body: some View {
        let form = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            form.fill(Look.pad).overlay(form.strokeBorder(Color(white: 0.115), lineWidth: 1))
                .overlay(form.inset(by: 1).stroke(LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.06)), lineWidth: 2))
                .overlay(alignment: .bottom) { Rectangle().fill(Color(white: 0.115)).frame(width: 1, height: 26) }
                .background(form.fill(.white.opacity(0.14)).offset(y: 1))
            Text("Drag to move the mouse, tap to click").font(.system(size: 15)).foregroundStyle(Look.quiet).opacity(pilot.moved ? 0 : 1).animation(.easeOut(duration: 0.3), value: pilot.moved).allowsHitTesting(false).accessibilityHidden(true)
            Fingers(pilot: pilot).clipShape(form)
        }
    }
    struct Fingers: UIViewRepresentable {
        let pilot: Pilot
        func makeUIView(context: Context) -> PadView { PadView(pilot) }
        func updateUIView(_ v: PadView, context: Context) { v.isUserInteractionEnabled = context.environment.isEnabled }
    }
}
/// Hands every finger on, and shows where it is.
final class PadView: UIView {
    private let pilot: Pilot
    private var lights: [ObjectIdentifier: UIView] = [:]
    init(_ p: Pilot) {
        pilot = p; super.init(frame: .zero); isMultipleTouchEnabled = true
        isAccessibilityElement = true; accessibilityLabel = "Trackpad"; accessibilityIdentifier = "pad"; accessibilityTraits = .allowsDirectInteraction
    }
    required init?(coder: NSCoder) { fatalError() }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        for x in t {
            let v = UIView(frame: CGRect(x: 0, y: 0, width: 46, height: 46)); v.backgroundColor = UIColor(white: 1, alpha: 0.13); v.layer.cornerRadius = 23; v.center = x.location(in: self); v.isUserInteractionEnabled = false
            addSubview(v); lights[ObjectIdentifier(x)] = v
        }
        pilot.desk?.padTouched(.down, t, in: self)
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { for x in t { lights[ObjectIdentifier(x)]?.center = x.location(in: self) }; pilot.desk?.padTouched(.move, t, in: self) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { gone(t); pilot.desk?.padTouched(.up, t, in: self) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { gone(t); pilot.desk?.padTouched(.lost, t, in: self) }
    private func gone(_ t: Set<UITouch>) { for x in t { if let v = lights.removeValue(forKey: ObjectIdentifier(x)) { UIView.animate(withDuration: 0.22) { v.alpha = 0 } completion: { _ in v.removeFromSuperview() } } } }
}

// MARK: apps

struct AppsPanel: View {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    @Binding var searching: Bool
    @State private var text = ""
    @FocusState private var focused: Bool
    private var list: [AppItem] {
        let t = text.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return machine.apps.filter { $0.name.localizedCaseInsensitiveContains(t) } }
        let f = machine.favourites, k = Set(f.map(\.id)); return f + machine.apps.filter { !k.contains($0.id) }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(Look.plain(16)).foregroundStyle(Look.quiet)
                    TextField("", text: $text, prompt: Text("Find an app or game").foregroundStyle(Look.quiet)).font(.system(size: 16)).foregroundStyle(Look.text).focused($focused).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.go).accessibilityIdentifier("find")
                        .onSubmit { if !text.isEmpty, let a = list.first { start(a) } }
                    if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Look.quiet).frame(width: 30, height: 42).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityLabel("Clear") }
                }.padding(.leading, 14).padding(.trailing, 6).frame(height: 42).background(Color(white: 0.105), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle()).onTapGesture { focused = true }
                if searching { Button("Done") { focused = false }.font(Look.plain(16)).foregroundStyle(Look.text).frame(height: 42).padding(.horizontal, 6).accessibilityIdentifier("find done") }
            }
            ScrollView {
                if list.isEmpty { Nothing(icon: "magnifyingglass", text: machine.apps.isEmpty ? "The PC's apps appear here in a moment." : "Nothing is called that there.") }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: 4), spacing: 16) {
                    ForEach(list) { a in
                        Button { start(a) } label: {
                            VStack(spacing: 7) { AppIcon(icons: machine.icons, app: a, size: 54); Text(a.name).font(.system(size: 13)).foregroundStyle(Look.text).lineLimit(1) }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        }.buttonStyle(Nudge()).accessibilityLabel(a.name).accessibilityIdentifier("app \(a.name)").appMenu(machine, a)
                    }
                }.padding(.top, 18).padding(.bottom, 12)
            }.scrollIndicators(.hidden).scrollDismissesKeyboard(.never)
        }
        .onChange(of: focused) { _, f in withAnimation(Look.ease) { searching = f } }.onDisappear { searching = false }
    }
    private func start(_ a: AppItem) { machine.start(a); if model.demo { model.say("\(a.name) starts") }; focused = false; text = "" }
}
extension View {
    /// Held: whether it stands ready at the front.
    func appMenu(_ m: Machine, _ a: AppItem) -> some View {
        contextMenu { let on = m.pinned.contains(a.id); Button(on ? "Don't keep at the front" : "Keep at the front", systemImage: on ? "pin.slash" : "pin") { m.pin(a) } }
    }
}
