import SwiftUI

/// Where Reach begins: the PCs on their shelves, what came from them, and the settings.
struct HomeView: View {
    @ObservedObject var model: Model
    @Binding var tab: Tab
    enum Tab: Hashable { case pcs, files, settings }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                switch tab {
                case .pcs: ShelvesView(model: model)
                case .files: ReceivedView(model: model)
                case .settings: SettingsView(model: model, guardian: model.guardian)
                }
                // What is scrolled away fades out under the clock.
                LinearGradient(colors: [Look.wallTop, Look.wallTop.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 12).allowsHitTesting(false)
            }
            Tabs(all: [(Tab.pcs, "PCs"), (.files, "Files"), (.settings, "Settings")], now: tab) { tab = $0 }
                .padding(.top, 10).padding(.horizontal, 24).frame(maxWidth: 560).frame(maxWidth: .infinity)
                .background { Look.deck.ignoresSafeArea().shadow(color: .black.opacity(0.35), radius: 9, y: -4) }
        }
        .background { Look.wall.ignoresSafeArea() }
        .background { if model.demo { Color.clear.accessibilityElement().accessibilityIdentifier("sound check").accessibilityValue(model.heard) } }
    }
}

/// The name of a page, and maybe one key beside it.
struct Title<End: View>: View {
    let text: String
    @ViewBuilder var end: End
    var body: some View {
        HStack { Text(text).font(Look.name(30)).foregroundStyle(Look.text).accessibilityAddTraits(.isHeader); Spacer(); end }.padding(.horizontal, 20).frame(height: 60)
    }
}

// MARK: the shelves

struct ShelvesView: View {
    @ObservedObject var model: Model
    @State private var adds = false
    @State private var menu: Machine?
    @State private var silent: Machine?
    private var rest: [[Machine]] { let l = Array(model.machines.dropFirst()); return stride(from: 0, to: l.count, by: 2).map { Array(l[$0..<min($0 + 2, l.count)]) } }

    var body: some View {
        ScrollViewReader { r in
            ScrollView {
                VStack(spacing: 0) {
                    Title(text: "Your PCs") {
                        Button { model.pairProblem = nil; adds = true } label: { Image(systemName: "plus").font(Look.plain(18)).frame(width: 44, height: 40) }.buttonStyle(Cap()).accessibilityLabel("Add a PC").accessibilityIdentifier("add")
                    }
                    if let m = model.machines.first { MainShelf(model: model, machine: m, open: open) { menu = m }.id(m.id).padding(.top, 8) } else { empty }
                    ForEach(rest, id: \.first!.id) { two in PairShelf(model: model, two: two, open: open) { menu = $0 }.id(two[0].id).padding(.top, 34) }
                    if let m = model.machines.first { AppShelf(model: model, machine: m).padding(.top, 34) }
                }.padding(.bottom, 40)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            .refreshable { model.again(); model.glance(true) }
            .onAppear {
                model.glance(true)
                if model.stage == .closing, let m = model.now, let i = model.machines.firstIndex(where: { $0 === m }), i > 0 { r.scrollTo(model.machines[i - (i + 1) % 2].id, anchor: .center) }
            }
            .onDisappear { model.glance(false) }
            .sheet(isPresented: $adds) { AddView(model: model) { m in adds = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { withAnimation(Look.ease) { r.scrollTo(m.id, anchor: .bottom) } } } }
            .sheet(item: $menu) { MachineView(model: model, machine: $0) { m in menu = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { open(m) } } }
            .sheet(item: $silent) { m in SilentView(machine: m) { silent = nil } }
        }
    }
    private func open(_ m: Machine) {
        // Still looking: the small laptop opens and says so. Nobody there: say what to do about it.
        if m.there || !m.missed && m.state != .off && !m.asleep { model.enter(m) } else { silent = m }
    }
    private var empty: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 90)
            Drawing(laptop: true, width: 250, aspect: 1.6) { Color.clear }
            Rectangle().fill(Look.shelf).frame(height: 30).overlay(alignment: .top) { Rectangle().fill(Look.edge).frame(height: 1) }.shadow(color: .black.opacity(0.4), radius: 9, y: 9)
            Text("Pair your first PC").font(Look.name(20)).foregroundStyle(Look.text).padding(.top, 36)
            Text("Open Reach on the PC and choose Pair an iPhone. You do this once for each PC, at home or away.").font(.system(size: 16)).foregroundStyle(Look.quiet).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.horizontal, 36)
            Button("Type its code") { model.pairProblem = nil; adds = true }.buttonStyle(Main(wide: false)).padding(.top, 20).accessibilityIdentifier("pair first")
        }
    }
}

/// A PC as it stands there: a laptop, or a screen on its foot.
struct Drawing<Inside: View>: View {
    let laptop: Bool, width: Double, aspect: Double
    @ViewBuilder var inside: Inside
    private var small: Bool { width < 220 }
    private var rim: Double { small ? 5 : 7 }
    private func metal(_ a: Double, _ b: Double, _ c: Double) -> LinearGradient { LinearGradient(stops: [.init(color: Color(white: a), location: 0), .init(color: Color(white: b), location: 0.14), .init(color: Color(white: b * 0.85), location: 0.55), .init(color: Color(white: c), location: 1)], startPoint: .top, endPoint: .bottom) }
    var body: some View {
        VStack(spacing: 0) {
            let round = small ? 7.0 : 12.0, lid = UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: laptop ? 0 : round, bottomTrailingRadius: laptop ? 0 : round, topTrailingRadius: round, style: .continuous)
            ZStack {
                Color(white: 0.024)
                // The dark glass catches a little light.
                GeometryReader { g in Path { p in let w = g.size.width, h = g.size.height; p.move(to: .zero); p.addLine(to: CGPoint(x: w * 0.44, y: 0)); p.addLine(to: CGPoint(x: w * 0.2, y: h)); p.addLine(to: CGPoint(x: 0, y: h)) }.fill(.white.opacity(0.055)) }
                inside
            }
            .frame(width: width, height: (width / aspect).rounded()).clipShape(RoundedRectangle(cornerRadius: small ? 2 : 4))
            .padding(rim).background(Color(white: 0.045), in: lid).overlay(lid.stroke(Color(white: 0.34), lineWidth: 1))
            if laptop {
                let k = width / 300
                UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 12 * k, bottomTrailingRadius: 12 * k, topTrailingRadius: 2, style: .continuous).fill(metal(0.5, 0.34, 0.16)).frame(width: width + 58 * k, height: max(8, 15 * k))
                    .overlay(alignment: .top) { UnevenRoundedRectangle(bottomLeadingRadius: 5 * k, bottomTrailingRadius: 5 * k).fill(Color(white: 0.18)).frame(width: 62 * k, height: 5 * k) }
            } else {
                let k = width / 150
                Rectangle().fill(LinearGradient(colors: [Color(white: 0.15), Color(white: 0.25), Color(white: 0.21)], startPoint: .top, endPoint: .bottom)).frame(width: 30 * k, height: 26 * min(k, 1.3))
                UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3).fill(metal(0.47, 0.29, 0.23)).frame(width: 82 * k, height: 6)
            }
        }
    }
}
/// A PC with its own screen on it. From here it grows when it is opened.
struct Standing: View {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    let width: Double
    var body: some View {
        let s = machine.screen
        Drawing(laptop: machine.laptop, width: width, aspect: s.width > 0 && s.height > 0 ? min(2.4, max(1.2, Double(s.width) / Double(s.height))) : 16 / 9) {
            Glass(player: machine.player, mine: model.stage == .home || model.now !== machine).opacity(machine.there && machine.pictured ? 1 : 0).animation(.easeOut(duration: 0.25), value: machine.pictured)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { if model.stage != .opening { model.spots[machine.id] = $0 } }
        }
    }
}

struct Slab<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.frame(maxWidth: 560).frame(maxWidth: .infinity).background(Look.shelf).overlay(alignment: .top) { Rectangle().fill(Look.edge).frame(height: 1) }
            .background { Rectangle().fill(.black.opacity(0.6)).offset(y: 2).shadow(color: .black.opacity(0.55), radius: 10, y: 10) }
    }
}
/// What is written on the shelf's edge: whose place it is, and how it is.
struct Plaque: View {
    @ObservedObject var machine: Machine
    let open: () -> Void, menu: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(machine.name).font(Look.name(18)).foregroundStyle(Look.text).lineLimit(1).truncationMode(.tail)
                    HStack(spacing: 7) {
                        Circle().fill(machine.there ? Look.good : Look.ink).overlay { if !machine.there { Circle().strokeBorder(Look.quiet.opacity(0.7), lineWidth: 1.5) } }.frame(width: 7, height: 7)
                        Text(line).font(.system(size: 14)).monospacedDigit().foregroundStyle(Look.quiet).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 46).contentShape(Rectangle())
            }.buttonStyle(Press()).accessibilityIdentifier("name \(machine.name)")
            Button(action: menu) { Image(systemName: "ellipsis").font(Look.plain(17)).foregroundStyle(Look.quiet).frame(width: 44, height: 46).contentShape(Rectangle()) }.buttonStyle(Press()).accessibilityLabel("More for \(machine.name)").accessibilityIdentifier("more \(machine.name)")
        }
    }
    private var line: String {
        switch machine.state {
        case .off: return machine.asleep ? "Asleep" : machine.ended == nil ? "Not connected" : "Ended by the PC"
        case .looking, .interrupted: return machine.asleep ? "Asleep" : machine.missed ? "Asleep or off" : machine.state == .looking ? "Connecting" : "Connection lost"
        case .connected:
            var s = [machine.far ? "On, away" : "On, at home"]
            if machine.status?.nobody == true { s.append("not signed in") } else if machine.status?.locked == true { s.append("locked") } else if let b = machine.status?.battery { s.append("\(b)%") }
            return s.joined(separator: ", ")
        }
    }
}

/// The main PC, with the keys that need no look at its screen.
struct MainShelf: View {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    let open: (Machine) -> Void, menu: () -> Void
    @State private var sends = false
    var body: some View {
        VStack(spacing: 0) {
            Button { open(machine) } label: { Standing(model: model, machine: machine, width: 300) }.buttonStyle(Nudge()).accessibilityLabel("Open \(machine.name)").accessibilityIdentifier("open")
            Slab {
                VStack(spacing: 8) {
                    Plaque(machine: machine, open: { open(machine) }, menu: menu).padding(.trailing, -12)
                    HStack(spacing: 8) {
                        key("lock", "Lock") { machine.power(.lock) }.disabled(!machine.there)
                        Button { machine.mute() } label: { Legend(icon: machine.status?.muted == true ? "speaker.slash" : "speaker.wave.2", name: "Mute") }.buttonStyle(Cap(lit: machine.status?.muted == true)).accessibilityIdentifier("Mute").disabled(!machine.person)
                        key("square.and.arrow.up", "Send") { sends = true }.disabled(!machine.person)
                        key("doc.on.clipboard", "Clipboard") { machine.sendClip() }.disabled(!machine.person).accessibilityHint("Puts what you copied on this iPhone on the PC's clipboard")
                    }
                }.padding(.horizontal, 20).padding(.top, 9).padding(.bottom, 16)
            }
        }.sending(machine, $sends)
    }
    private func key(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View { Button(action: act) { Legend(icon: icon, name: name) }.buttonStyle(Cap()).accessibilityIdentifier(name) }
}
/// Two more of them side by side.
struct PairShelf: View {
    @ObservedObject var model: Model
    let two: [Machine]
    let open: (Machine) -> Void, menu: (Machine) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(two) { m in Button { open(m) } label: { Standing(model: model, machine: m, width: m.laptop ? 134 : 145) }.buttonStyle(Nudge()).accessibilityLabel("Open \(m.name)").accessibilityIdentifier("open \(m.name)").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, m.laptop ? 16 : 20) }
                if two.count < 2 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }.frame(maxWidth: 560)
            Slab {
                HStack(spacing: 0) {
                    ForEach(two) { m in Plaque(machine: m, open: { open(m) }, menu: { menu(m) }).padding(.leading, 20).padding(.trailing, 2).frame(maxWidth: .infinity).overlay(alignment: .leading) { if m !== two[0] { Rectangle().fill(Look.ink).frame(width: 1).overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.07)).frame(width: 1).offset(x: 1) } } } }
                    if two.count < 2 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }.padding(.top, 9).padding(.bottom, 11)
            }
        }
    }
}
/// What is started most on the main PC stands ready.
struct AppShelf: View {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    private var four: [AppItem] { Array(machine.favourites.prefix(4)) }
    var body: some View {
        if machine.person, !four.isEmpty {
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(four) { a in
                        Button { start(a) } label: { AppIcon(icons: machine.icons, app: a, size: 50).frame(maxWidth: .infinity).contentShape(Rectangle()) }.buttonStyle(Nudge()).accessibilityLabel("Start \(a.name)").accessibilityIdentifier("start \(a.name)").appMenu(machine, a)
                    }
                    ForEach(four.count..<4, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }.padding(.horizontal, 12).padding(.bottom, 3).frame(maxWidth: 560)
                Slab {
                    HStack(spacing: 0) {
                        ForEach(four) { a in Text(a.name).font(Look.plain(13)).foregroundStyle(Look.text).lineLimit(1).padding(.horizontal, 3).frame(maxWidth: .infinity).accessibilityHidden(true) }
                        ForEach(four.count..<4, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }.padding(.horizontal, 12).frame(height: 40)
                }
            }
        }
    }
    private func start(_ a: AppItem) { machine.start(a); model.enter(machine) }
}

// MARK: one PC

struct MachineView: View {
    @ObservedObject var model: Model
    @ObservedObject var machine: Machine
    let open: (Machine) -> Void
    @State private var asks: Power?
    @State private var removes = false
    @State private var sends = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            line("display", "Open") { open(machine) }
            if machine.person { line("square.and.arrow.up", "Send photos or files") { sends = true } }
            if machine.there {
                line("lock", "Lock") { machine.power(.lock); dismiss() }
                line("moon", "Sleep") { asks = .sleep }
                line("arrow.clockwise", "Restart") { asks = .restart }
                line("power", "Shut down") { asks = .shutDown }
            }
            if machine.state != .off { line("iphone.slash", "Disconnect") { machine.disconnect(parted: true); dismiss() } }
            if model.machines.first !== machine { line("arrow.up.to.line", "Put on the top shelf") { dismiss(); model.first(machine) } }
            Button { removes = true } label: { Row(icon: "trash", name: "Remove from this iPhone", colour: Look.bad) }.buttonStyle(Press()).lined(true).accessibilityIdentifier("remove")
        }
        .plate(machine.name).asking($asks, machine) { dismiss() }.sending(machine, $sends)
        .confirmationDialog("Remove \(machine.name)?", isPresented: $removes, titleVisibility: .visible) { Button("Remove", role: .destructive) { dismiss(); model.forget(machine) } } message: { Text("To use it again from this iPhone, you'd pair it with a new code.") }
    }
    private func line(_ icon: String, _ name: String, _ act: @escaping () -> Void) -> some View { Button(action: act) { Row(icon: icon, name: name) }.buttonStyle(Press()).lined().accessibilityIdentifier("do \(name)") }
}
/// Nobody answers there.
struct SilentView: View {
    @ObservedObject var machine: Machine
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(machine.trouble ?? machine.ended.map { $0 + "." } ?? (machine.state == .off && !machine.asleep ? "It's paired, but not connected right now." : "Reach can't wake a sleeping PC. Press a key on it, and it comes back here by itself."))
                .font(.system(size: 16)).foregroundStyle(Look.text.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            Button(machine.state == .off ? "Connect" : "Look again") { machine.again(); done() }.buttonStyle(Main()).accessibilityIdentifier("again")
        }.padding(.horizontal, 20).padding(.bottom, 8).plate(machine.state == .off && !machine.asleep ? machine.name : machine.asleep ? "\(machine.name) is asleep" : "\(machine.name) doesn't answer")
    }
}
/// What can't be taken back is asked about once.
struct Asking: ViewModifier {
    @Binding var asks: Power?
    let machine: Machine, done: () -> Void
    func body(content: Content) -> some View {
        content.confirmationDialog(asks == .sleep ? "Put \(machine.name) to sleep?" : asks == .restart ? "Restart \(machine.name)?" : "Shut \(machine.name) down?", isPresented: Binding(get: { asks != nil }, set: { if !$0 { asks = nil } }), titleVisibility: .visible, presenting: asks) { p in
            Button(p == .sleep ? "Sleep" : p == .restart ? "Restart" : "Shut down", role: p == .sleep ? nil : .destructive) { machine.power(p); done() }
        } message: { p in Text(p == .sleep ? "You can't wake it from here. Someone has to press a key on the PC." : p == .restart ? "Unsaved work on the PC may be lost. Reach is back after about a minute." : "Unsaved work on the PC may be lost, and someone has to turn it on again.") }
    }
}
extension View { func asking(_ p: Binding<Power?>, _ m: Machine, done: @escaping () -> Void = {}) -> some View { modifier(Asking(asks: p, machine: m, done: done)) } }

// MARK: one more PC

struct AddView: View {
    @ObservedObject var model: Model
    let done: (Machine) -> Void
    @State private var code = ""
    private var letters: [Character] { Array(code) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("On the PC, open Reach and choose Pair an iPhone. Type the code it shows.").font(.system(size: 16)).foregroundStyle(Look.text.opacity(0.8)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20)
            display.padding(.horizontal, 20).padding(.top, 14)
            if let p = model.pairProblem { Text(p).font(.system(size: 15)).foregroundStyle(Look.bad).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.top, 10).accessibilityIdentifier("pair problem") }
            Keys(kind: .code) { press($0) }.frame(height: 4 * 46 + 3 * 6).padding(.horizontal, 12).padding(.top, 16).disabled(model.pairing).opacity(model.pairing ? 0.4 : 1)
            Text("No Reach on that PC yet? It's free at github.com/Seifonyx/Reach").font(.system(size: 14)).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.top, 16)
        }.plate("Add a PC").interactiveDismissDisabled(model.pairing)
    }
    private var display: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.02)).overlay(alignment: .bottom) { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.07), lineWidth: 1) }
            if model.pairing { HStack(spacing: 12) { ProgressView().tint(Look.text); Text("Looking for the PC").font(Look.plain(17)).foregroundStyle(Look.text) } } else {
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { g in
                        if g > 0 { Spacer(minLength: 4) }
                        HStack(spacing: 0) { ForEach(0..<4, id: \.self) { k in
                            let n = g * 4 + k
                            Text(n < letters.count ? String(letters[n]) : "\u{00B7}").font(.system(size: 22, weight: .medium, design: .monospaced)).foregroundStyle(n < letters.count ? Look.text : Look.quiet.opacity(0.5)).frame(width: 17, height: 30)
                                .overlay(alignment: .bottom) { if n == letters.count { Rectangle().fill(Look.text).frame(height: 2) } }
                        } }
                    }
                }.padding(.horizontal, 16)
            }
        }.frame(height: 62).accessibilityElement(children: .ignore).accessibilityLabel("Code from the PC").accessibilityValue(Code.pretty(code)).accessibilityIdentifier("code")
    }
    private func press(_ k: Key) {
        switch k.what {
        case .text(let s): code = String(Code.clean(code + s).prefix(16)); model.pairProblem = nil
        case .key(8): code = String(code.dropLast())
        case .paste: if let s = UIPasteboard.general.string { code = String(Code.clean(s).prefix(16)); model.pairProblem = nil }
        default: return
        }
        if code.count == 16, !model.demo { model.pair(code) { done($0) } }
    }
}
